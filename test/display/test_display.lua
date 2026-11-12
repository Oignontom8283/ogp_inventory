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

    T.test("what is drawn along a rounded corner follows the curve: the close button under the mouse and the line along a card", function()
        local world, _, client = setup({ ui = true })
        local env = client.env
        local Skin = env.OGP.Inventory.Skin

        -- the line along the top of a card: three rows, each shorter at the ends where the plate curves, none outside the plate
        client:ClearDrawn()
        Skin.Stripe(2, 2, 240, 3, 6, env.Color(93, 159, 212))
        local rows = {}
        for _, call in ipairs(client.drawn) do if call[1] == "rect" then rows[#rows + 1] = call end end
        T.eq(#rows, 3)
        T.truthy(rows[1][2] > 2, "the first row starts in from the corner")
        T.truthy(rows[1][2] >= rows[2][2] and rows[2][2] >= rows[3][2], "and each lower row comes out more")
        for _, call in ipairs(rows) do
            T.truthy(call[2] >= 2 and call[2] + call[4] <= 242, "never outside the plate")
            T.eq(call[5], 1)
        end

        -- the close button under the mouse: red, inside the frame of the window, along the curve of its corner
        local D = env.OGP.Inventory.Display
        D.Open()
        world:Flush()
        local window = env.OGP.Inventory.Window()
        local cx, cy, cw, ch = window:_CloseRect()
        local sx, sy = window:LocalToScreen(cx + cw / 2, cy + ch / 2)
        client:MoveMouse(sx, sy)
        client:ClearDrawn()
        window:Paint(window:GetWide(), window:GetTall())
        local w = window:GetWide()
        local seen = 0
        for _, call in ipairs(client.drawn) do
            local c = call[6]
            if call[1] == "rect" and c and c.r == 196 and c.g == 43 and c.b == 28 then
                seen = seen + 1
                T.truthy(call[3] >= 2, "not over the frame at the top")
                T.truthy(call[2] + call[4] <= w - 2, "nor over the frame at the right")
            end
        end
        T.truthy(seen > 0, "red under the mouse")
    end)
end
