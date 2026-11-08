return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local function walk(panel, class, test, out)
        out = out or {}
        if panel.ComponentName == class and (not test or test(panel)) then out[#out + 1] = panel end
        for _, child in ipairs(panel:GetChildren()) do walk(child, class, test, out) end
        return out
    end

    local function view(log, name)
        local open = false
        return {
            name = name,
            Open = function() open = true; log[#log + 1] = name .. " open" end,
            Close = function() open = false; log[#log + 1] = name .. " close" end,
            IsOpen = function() return open end,
        }
    end

    T.test("any addon brings its own display, the key opens the one that is active, and the one that was open is closed", function()
        local _, _, client = setup()
        local D = client.env.OGP.Inventory.Display
        local log = {}
        D.Register("a.one", view(log, "one"))
        D.Register("a.two", view(log, "two"))
        T.eq(#D.List(), 2)

        T.truthy(D.SetActive("a.one"))
        D.Toggle()
        T.truthy(D.IsOpen())
        D.Toggle()
        T.falsy(D.IsOpen())
        D.Open()
        T.truthy(D.SetActive("a.two"), "the other one is chosen while the first is open")
        T.falsy(D.Get("a.one").IsOpen(), "so the first one is closed")
        D.Toggle()
        T.eq(table.concat(log, ", "), "one open, one close, one open, one close, two open")
        T.eq(D.GetActive(), "a.two")

        local ok, why = D.SetActive("a.nothing")
        T.eq(ok, false)
        T.contains(why, "no display called")
        T.raises(function() D.Register("", {}) end, "give an id")
        T.raises(function() D.Register("x", { Open = function() end }) end, "must be a function")
    end)

    T.test("a display is told when the active one changes", function()
        local _, _, client = setup()
        local D = client.env.OGP.Inventory.Display
        local seen
        client.env.hook.Add("OGPInventory.DisplayChanged", "test", function(id) seen = id end)
        D.Register("a.one", view({}, "one"))
        D.SetActive("a.one")
        T.eq(seen, "a.one")
    end)

    T.test("an addon says which parts of the inventory must not be shown, and takes it back", function()
        local _, _, client = setup()
        local D = client.env.OGP.Inventory.Display
        T.falsy(D.IsHidden("inventory"))
        D.Hide("inventory", "my_addon")
        T.truthy(D.IsHidden("inventory"))
        D.Hide("inventory", "other_addon")
        D.Show("inventory", "my_addon")
        T.truthy(D.IsHidden("inventory"), "hidden as long as one addon hides it")
        D.Show("inventory", "other_addon")
        T.falsy(D.IsHidden("inventory"))
        D.Hide("hotbar", "my_addon")
        D.Hide("weaponselect", "my_addon")
        T.truthy(D.IsHidden("hotbar") and D.IsHidden("weaponselect"))
        T.raises(function() D.Hide("nonsense", "x") end, "is not a part")
        T.raises(function() D.Hide("inventory") end, "which addon")
    end)

    T.test("the display that comes with the addon is a window: items, category, model, actions, what is carried", function()
        local world, server, client, ply, Inv = setup({ ui = true })
        local D = client.env.OGP.Inventory.Display
        local C = client.env.OGP.Inventory.Client
        local UI = client.env.OGP.UI
        ply.ammo = { Pistol = 30 }
        ply:Give("weapon_pistol")
        for _ = 1, 3 do Inv.Take(ply, prop(server.env, { mass = 4 })) end
        Inv.Take(ply, prop(server.env, { model = "models/props_junk/crate.mdl", mass = 2 }))
        world:Flush()

        T.eq(D.GetActive(), "ogp_inventory.default")
        client:Press(client.env.KEY_I)
        world:Flush()
        local window = UI.Windows.Get("ogp_inventory.window")
        T.truthy(window:IsOpen(), "the key opens it")

        local list = walk(window, "Table")[1]
        T.eq(#list:GetRows(), 2)
        T.eq(list:GetRows()[1].name, "oildrum001")
        T.eq(list:GetRows()[1].count, "x3")
        T.eq(list:GetRows()[1].weight, "12.0")
        local texts = {}
        for _, l in ipairs(walk(window, "Label")) do texts[#texts + 1] = l:GetText() end
        T.contains(table.concat(texts, "|"), "Slots 2 / 30")
        T.contains(table.concat(texts, "|"), "Pistol  x30", "the ammunition carried")
        T.contains(table.concat(texts, "|"), "weapon_pistol", "the weapon carried")

        -- an item is chosen: its model, its name, its actions
        list:SetValue(list:GetRows()[1].id)
        world:Flush()
        local model = walk(window, "Model")[1]
        T.eq(model:GetModel(), "models/props_c17/oildrum001.mdl")
        local buttons = {}
        for _, b in ipairs(walk(window, "Button")) do buttons[#buttons + 1] = b:GetText() end
        T.contains(table.concat(buttons, "|"), "Place|Place x3")

        -- the buttons really ask the server
        local place
        for _, b in ipairs(walk(window, "Button")) do if b:GetText() == "Place" then place = b end end
        ply.traceHit = { pos = server.env.Vector(100, 0, 0) }
        place:DoClick()
        world:Flush()
        T.eq(Inv.Find(ply, list:GetRows()[1].id).count, 2)

        for _, b in ipairs(walk(window, "Button")) do
            if b:GetText() == "Store" then b:DoClick() break end
        end
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 0, "the ammunition went in the inventory")

        -- the category filter
        local select = walk(window, "Dropdown")[1]
        select:SetValue("ammo")
        world:Flush()
        T.eq(#walk(window, "Table")[1]:GetRows(), 1)
        T.eq(walk(window, "Table")[1]:GetRows()[1].name, "Pistol ammunition")

        client:Release(client.env.KEY_I)
        client:Press(client.env.KEY_I)
        T.falsy(window:IsOpen(), "the key closes it")
    end)

    T.test("another display replaces the window, and an addon can hide the window altogether", function()
        local world, _, client = setup({ ui = true })
        local D = client.env.OGP.Inventory.Display
        local UI = client.env.OGP.UI
        local window = UI.Windows.Get("ogp_inventory.window")

        D.Hide("inventory", "my_addon")
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        T.falsy(window:IsOpen(), "hidden: the key does not show it")
        D.Show("inventory", "my_addon")
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        T.truthy(window:IsOpen())

        local log = {}
        D.Register("my_addon.own", view(log, "own"))
        D.SetActive("my_addon.own")
        T.falsy(window:IsOpen(), "the window is closed when another display takes over")
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        T.eq(log[#log], "own open")
        T.falsy(window:IsOpen())
    end)

    T.test("without OGP UI the inventory still works, there is just no window of its own", function()
        local world, server, client, ply, Inv = setup()
        T.eq(client.env.OGP.UI, nil)
        T.truthy(Inv.Take(ply, prop(server.env)))
        world:Flush()
        T.eq(#client.env.OGP.Inventory.Client.GetState().items, 1)
        client:Press(client.env.KEY_I)
        T.falsy(client.env.OGP.Inventory.Display.IsOpen())
    end)
end
