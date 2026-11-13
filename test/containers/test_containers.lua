return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    -- a player with 5 crates in cell 1, a barrel in cell 2, a pistol in cell 3 and 50 pistol rounds in cell 4; a chest of 12 cells near them
    local function opened(opts)
        opts = opts or {}
        local world, server, client, ply, Inv = setup({ ui = true })
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.Add(ply, Inv.NewItem(handler, "crate", {}, { model = "models/crate.mdl", count = 5, weight = 1 }))
        Inv.Add(ply, Inv.NewItem(handler, "barrel", {}, { model = "models/barrel.mdl", count = 1, weight = 1 }))
        local pistol = server.env.ents.Create("weapon_pistol")
        pistol:Spawn()
        Inv.Take(ply, pistol)
        Inv.Add(ply, Inv.Ammo.NewItem("Pistol", 50))
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 12, name = "Safe", categories = opts.categories, key = opts.key })
        world:Flush()
        return world, server, client, ply, Inv, chest, client.env.OGP.Inventory.Client, client.env.OGP.Inventory
    end

    local function open(world, Inv, ply, chest)
        local ok, why = Inv.Containers.Open(ply, chest)
        world:Flush()
        return ok, why
    end

    local function layout(items)
        local sorted = {}
        for _, it in ipairs(items) do sorted[#sorted + 1] = it end
        table.sort(sorted, function(a, b) return a.slot < b.slot end)
        local list = {}
        for _, it in ipairs(sorted) do list[#list + 1] = it.slot .. ":" .. it.name .. "x" .. it.count end
        return table.concat(list, " ")
    end

    -- Opening ---------------------------------------------------------------------------------------------------------------------------

    T.test("a prop made a chest is opened by a player who is near, and the client is told what is in it", function()
        local world, _, _, ply, Inv, chest, C = opened()
        T.truthy(Inv.Containers.Find(chest))
        T.eq(C.GetState().container, nil, "closed at first")
        local ok = open(world, Inv, ply, chest)
        T.truthy(ok)
        local container = C.GetState().container
        T.truthy(container)
        T.eq(container.name, "Safe")
        T.eq(container.cells, 12)
        T.eq(#container.items, 0)
        T.eq(Inv.Containers.Opened(ply), chest)
        T.truthy(Inv.Containers.Close(ply))
        world:Flush()
        T.eq(C.GetState().container, nil)
    end)

    T.test("a chest is refused when it is too far, locked to someone else, or an addon says no; a prop that is not a chest is not one", function()
        local world, server, _, ply, Inv, chest = opened()
        chest:SetPos(server.env.Vector(5000, 0, 0))
        local ok, why = Inv.Containers.Open(ply, chest)
        T.eq(ok, false)
        T.eq(why, "that is too far")
        chest:SetPos(server.env.Vector(60, 0, 0))

        Inv.Containers.SetLocked(chest, true, "someone else")
        ok, why = Inv.Containers.Open(ply, chest)
        T.eq(why, "that is locked")
        Inv.Containers.SetLocked(chest, true, ply)
        T.truthy((Inv.Containers.Open(ply, chest)), "its owner may")
        Inv.Containers.Close(ply)
        Inv.Containers.SetLocked(chest, false)

        server.env.hook.Add("OGPInventory.CanOpenContainer", "t", function() return false, "closed for the night" end)
        ok, why = Inv.Containers.Open(ply, chest)
        T.eq(why, "closed for the night")
        server.env.hook.Remove("OGPInventory.CanOpenContainer", "t")

        local plain = prop(server.env)
        ok, why = Inv.Containers.Open(ply, plain)
        T.eq(why, "that is not a chest")
        T.eq(Inv.Containers.Find(plain), nil)

        -- a registered kind of chest: any entity that matches
        Inv.Containers.Register("test.barrels", { match = function(ent) return ent:GetModel() == "models/props_c17/oildrum001.mdl" end, cells = 6, name = function() return "Barrel" end })
        T.truthy(Inv.Containers.Find(plain))
        T.truthy((Inv.Containers.Open(ply, plain)))
        T.eq(Inv.Containers.Get(plain).cellCount, 6)
        T.eq(Inv.Containers.Get(plain).name, "Barrel")
        T.truthy(Inv.Containers.Unregister("test.barrels"))
        T.eq(Inv.Containers.Find(plain), nil)
        world:Flush()
    end)

    T.test("the use key pressed and let go opens a chest once, even if the game repeats the use while it is down", function()
        local world, server, _, ply, Inv, chest, C = opened()
        local env = server.env
        ply.traceHit = { entity = chest }
        ply.keys = { [env.IN_USE] = true }
        T.eq(env.hook.Run("PlayerUse", ply, chest), false, "the game does not do its own thing with it")
        world.time = world.time + 0.05
        env.hook.Run("PlayerUse", ply, chest) -- again, the key still down
        T.eq(Inv.Containers.Opened(ply), nil, "not while the key is down")
        ply.keys = {}
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        world:Flush()
        T.eq(Inv.Containers.Opened(ply), chest, "opened when it is let go")
        T.truthy(C.GetState().container)
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        T.eq(Inv.Containers.Opened(ply), chest, "a release with no press does nothing")
        T.eq(env.hook.Run("PlayerUse", ply, prop(env)), nil, "another prop is not touched")

        -- pressed on it, let go looking elsewhere: nothing
        Inv.Containers.Close(ply)
        world.time = world.time + 1
        env.hook.Run("PlayerUse", ply, chest)
        ply.traceHit = nil
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        T.eq(Inv.Containers.Opened(ply), nil, "not opened: the player looks elsewhere")
    end)

    T.test("a chest that cannot be carried says why when the key is held, and opens when it is let go; one someone uses is not carried", function()
        local world, server, _, ply, Inv, chest = opened()
        local env = server.env
        ply.traceHit = { entity = chest }
        local said
        env.hook.Add("OGPInventory.Message", "test", function(_, ok, text) if not ok then said = text end end)
        local replies = {}
        local reply = Inv.Reply
        Inv.Reply = function(p, ok, text) replies[#replies + 1] = text return reply(p, ok, text) end
        chest:GetPhysicsObject():EnableMotion(false)
        local function hold()
            ply.keys = { [env.IN_USE] = true }
            for _ = 1, 6 do
                env.hook.Run("PlayerUse", ply, chest)
                world.time = world.time + 0.1
            end
            ply.keys = {}
            env.hook.Run("KeyRelease", ply, env.IN_USE)
            world:Flush()
        end
        hold()
        T.eq(ply.carrying, nil, "not taken")
        T.eq(replies[1], "that is frozen", "told why")
        T.eq(Inv.Containers.Opened(ply), chest, "then opened")
        Inv.Containers.Close(ply)
        chest:GetPhysicsObject():EnableMotion(true)

        -- someone else looks in it: it is not carried
        local other = { IsValid = function() return true end, EyePos = function() return chest:GetPos() end, GetPos = function() return chest:GetPos() end,
            Alive = function() return true end }
        Inv.Containers.Open(other, chest)
        local ok, why = Inv.Containers.Carry(ply, chest)
        T.falsy(ok)
        T.eq(why, "someone is using it")
        Inv.Containers.Close(other)
        Inv.Reply = reply
    end)

    T.test("the use key that lets a carried chest go does not open it, and nobody opens a chest in someone's hands", function()
        local world, server, _, ply, Inv, chest = opened()
        local env = server.env
        ply.traceHit = { entity = chest }
        T.truthy(Inv.Containers.Carry(ply, chest))
        chest.IsPlayerHolding = function() return true end
        local ok, why = Inv.Containers.Open(ply, chest)
        T.falsy(ok)
        T.eq(why, "someone is carrying that")
        -- E pressed to let it go: the game lets it go, and the release does nothing more
        env.hook.Run("KeyPress", ply, env.IN_USE)
        chest.IsPlayerHolding = nil
        env.hook.Run("PlayerUse", ply, chest)
        world.time = world.time + 0.1
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        world:Flush()
        T.eq(Inv.Containers.Opened(ply), nil, "not opened")
        -- the next press opens it again
        world.time = world.time + 1
        env.hook.Run("PlayerUse", ply, chest)
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        T.eq(Inv.Containers.Opened(ply), chest)
    end)

    T.test("the use key held down on a chest takes it in hand as a prop, and does not open it", function()
        local world, server, _, ply, Inv, chest = opened()
        local env = server.env
        ply.keys = { [env.IN_USE] = true }
        for _ = 1, 10 do
            env.hook.Run("PlayerUse", ply, chest)
            world.time = world.time + 0.1
        end
        T.eq(ply.carrying, chest, "in hand")
        ply.keys = {}
        env.hook.Run("KeyRelease", ply, env.IN_USE)
        T.eq(Inv.Containers.Opened(ply), nil, "not opened")
        -- in hand, the key lets it go: the game does that
        chest.IsPlayerHolding = function() return true end
        T.eq(env.hook.Run("PlayerUse", ply, chest), nil)
        chest.IsPlayerHolding = nil

        -- frozen, or refused by the prop protection: nothing taken
        ply.carrying = nil
        chest:GetPhysicsObject():EnableMotion(false)
        T.falsy(Inv.Containers.Carry(ply, chest))
        chest:GetPhysicsObject():EnableMotion(true)
        env.hook.Add("AllowPlayerPickup", "test", function() return false end)
        T.falsy(Inv.Containers.Carry(ply, chest))
        env.hook.Remove("AllowPlayerPickup", "test")
        T.truthy(Inv.Containers.Carry(ply, chest))

        -- a press whose release was lost is forgotten: the next press does not take the chest at once
        ply.carrying = nil
        ply.keys = { [env.IN_USE] = true }
        env.hook.Run("PlayerUse", ply, chest)
        ply.keys = {}
        world.time = world.time + 2
        env.hook.Run("Think")
        ply.keys = { [env.IN_USE] = true }
        env.hook.Run("PlayerUse", ply, chest)
        world.time = world.time + 0.1
        env.hook.Run("PlayerUse", ply, chest)
        T.eq(ply.carrying, nil, "a new press")
    end)

    T.test("the window opens by itself, is wide enough for two grids, and gives its size back when the chest closes; closing the window closes the chest", function()
        local world, _, client, ply, Inv, chest, C = opened()
        local window = client.env.OGP.UI.Windows.Get("ogp_inventory.window")
        T.falsy(window:IsOpen())
        open(world, Inv, ply, chest)
        T.truthy(window:IsOpen(), "opened with the chest")
        local wide = window:GetWide()
        T.truthy(wide >= 1100, "two grids: " .. wide)
        Inv.Containers.Close(ply)
        world:Flush()
        T.truthy(window:GetWide() < wide, "narrow again")

        open(world, Inv, ply, chest)
        T.truthy(C.GetState().container)
        window:Close()
        world:Flush()
        T.eq(C.GetState().container, nil, "closing the window closes the chest")
        T.eq(Inv.Containers.Opened(ply), nil, "on the server too")
    end)

    -- Moving ---------------------------------------------------------------------------------------------------------------------------

    T.test("things go from the inventory to the chest and back at once, and the server agrees", function()
        local world, _, _, ply, Inv, chest, C = opened()
        open(world, Inv, ply, chest)
        C.MoveBetween("inv", 1, "ctr", 5, 5)
        T.eq(layout(C.GetState().container.items), "5:cratex5", "in the chest already")
        T.falsy(layout(C.GetState().items):find("1:crate", 1, true), "and gone from the inventory")
        T.eq(#Inv.Containers.Items(chest), 0, "the server has not heard")
        world:Flush()
        T.eq(layout(Inv.Containers.Items(chest)), "5:cratex5")
        T.eq(Inv.At(ply, 1), nil)
        T.eq(layout(C.GetState().container.items), "5:cratex5", "the server agrees")

        -- back, half of it, to the cell aimed at
        C.MoveBetween("ctr", 5, "inv", 9, 3)
        T.truthy(layout(C.GetState().items):find("9:cratex3", 1, true))
        T.eq(layout(C.GetState().container.items), "5:cratex2")
        world:Flush()
        T.eq(Inv.At(ply, 9).count, 3)
        T.eq(Inv.Containers.Items(chest)[1].count, 2)

        -- a stack of the same kind joins the one that is there, wherever it is dropped
        C.MoveBetween("inv", 9, "ctr", 7, 3)
        world:Flush()
        T.eq(layout(Inv.Containers.Items(chest)), "5:cratex5", "joined")
        T.eq(Inv.At(ply, 9), nil)
    end)

    T.test("inside the chest things move like in the inventory: a cell, a swap", function()
        local world, _, _, ply, Inv, chest, C = opened()
        open(world, Inv, ply, chest)
        C.MoveBetween("inv", 1, "ctr", 1, 5)
        C.MoveBetween("inv", 2, "ctr", 2, 1)
        world:Flush()
        C.MoveBetween("ctr", 1, "ctr", 8, 5)
        T.eq(layout(C.GetState().container.items), "2:barrelx1 8:cratex5")
        world:Flush()
        T.eq(layout(Inv.Containers.Items(chest)), "2:barrelx1 8:cratex5")
        C.MoveBetween("ctr", 2, "ctr", 8, 1)
        world:Flush()
        T.eq(layout(Inv.Containers.Items(chest)), "2:cratex5 8:barrelx1", "swapped")
    end)

    T.test("a full chest, a kind it does not take, or a move with no chest open is refused; the client knows what the chest takes and refuses at once", function()
        local world, _, client, ply, Inv, chest, C = opened({ categories = { "ammo" } })
        T.eq(select(1, Inv.Containers.Move(ply, false, 1, true, 1)), false, "no chest open")
        open(world, Inv, ply, chest)
        local said = #client.notifications
        C.MoveBetween("inv", 1, "ctr", 1, 5) -- crates: not ammunition
        T.eq(#C.GetState().container.items, 0, "never shown in the chest")
        T.truthy(layout(C.GetState().items):find("1:cratex5", 1, true), "still in the inventory")
        T.eq(#client.notifications, said + 1, "the player is told")
        T.contains(client.notifications[#client.notifications].text, "cannot go in there")
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 5, "nothing lost on the server")
        local ok, why = Inv.Containers.Move(ply, false, 1, true, 1, 5) -- asked of the server anyway
        T.falsy(ok)
        T.eq(why, "that cannot go in there")

        C.MoveBetween("inv", 4, "ctr", 1, 50) -- the ammunition: allowed
        world:Flush()
        T.eq(layout(Inv.Containers.Items(chest)), "1:Pistol ammunitionx50")

        -- full
        for slot = 2, 12 do
            Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.Ammo.NewItem("SMG" .. slot, 1), slot)
        end
        T.eq(#Inv.Containers.Items(chest), 12)
        T.eq(select(1, Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.Ammo.NewItem("Extra", 1))), false, "the chest is full")
    end)

    T.test("the chest tells everyone who has it open when something else changes it", function()
        local world, _, _, ply, Inv, chest, C = opened()
        open(world, Inv, ply, chest)
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 1 }), 4)
        world:Flush()
        T.eq(layout(C.GetState().container.items), "4:brickx3", "an addon put something in")
    end)

    T.test("a chest that is too far, a player who died, a chest that is removed: it is closed", function()
        local world, server, _, ply, Inv, chest, C = opened()
        open(world, Inv, ply, chest)
        ply.pos = server.env.Vector(4000, 0, 0)
        Inv.Containers.Check()
        world:Flush()
        T.eq(C.GetState().container, nil, "too far")
        T.eq(Inv.Containers.Opened(ply), nil)
        ply.pos = server.env.Vector(0, 0, 0)

        open(world, Inv, ply, chest)
        T.truthy(C.GetState().container)
        local lost
        server.env.hook.Add("OGPInventory.ContainerRemoved", "t", function(_, items) lost = #items end)
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 1 }))
        chest:Remove()
        server.env.hook.Run("EntityRemoved", chest)
        world:Flush()
        T.eq(C.GetState().container, nil, "removed")
        T.eq(lost, 1, "an addon is told what was in it")
    end)

    T.test("a chest with a key keeps what is in it for the next time", function()
        local world, server, _, ply, Inv, chest = opened({ key = "bank_1" })
        open(world, Inv, ply, chest)
        Inv.Containers.Move(ply, false, 1, true, 3, 5)
        Inv.Containers.SaveAll()
        local again = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(again, { cells = 12, name = "Safe", key = "bank_1" })
        T.eq(layout(Inv.Containers.Items(again)), "3:cratex5", "the same chest again")
        local other = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(other, { cells = 12, name = "Safe", key = "bank_2" })
        T.eq(#Inv.Containers.Items(other), 0, "another key, another chest")
    end)

    T.test("a request that is not about the chest cannot be made: no chest open, a cell that is not one, a count of nothing", function()
        local world, _, _, ply, Inv, chest = opened()
        T.eq(select(1, Inv.Containers.Move(ply, false, 1, true, 1)), false)
        open(world, Inv, ply, chest)
        T.eq(select(1, Inv.Containers.Move(ply, false, 99, true, 1)), false, "nothing in that cell")
        T.eq(select(1, Inv.Containers.Move(ply, true, 1, false, 1)), false, "the chest is empty")
        T.eq(select(1, Inv.Containers.Move(ply, false, 1, true, 500, 1)), true, "a cell far away: it goes where there is room")
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 4)
        T.eq(#Inv.Containers.Items(chest), 1)
    end)

    T.test("looking at a chest close enough shows its card: name, owner, how full, what it is, locked or not; not too far, not with the window open", function()
        local world, server, client, ply, Inv = setup({ ui = true })
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        local owner = ply
        chest.CPPIGetOwner = function() return owner end
        Inv.Containers.Make(chest, { cells = 12, name = "Basic Container", description = "A wooden crate to keep things in." })
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 3, weight = 1 }), 1)
        ply.traceHit = { entity = chest }
        local Card = client.env.OGP.Inventory.ContainerCard
        -- what the card says: every text of it, "" when it shows nothing
        local function shown()
            local card = Card.Update()
            local spec = card and card:GetSpec()
            if not spec then return "" end
            local texts = { spec.title, spec.subtitle, spec.description or "" }
            for _, stat in ipairs(spec.stats or {}) do texts[#texts + 1] = stat[1] .. " " .. stat[2] end
            for _, tag in ipairs(spec.tags or {}) do texts[#texts + 1] = tag[1] end
            for _, hint in ipairs(spec.hints or {}) do texts[#texts + 1] = hint end
            return table.concat(texts, "|")
        end
        local texts = shown()
        T.contains(texts, "Basic Container")
        T.contains(texts, "Owner: " .. ply:Nick())
        T.contains(texts, "Storage 1/12")
        T.contains(texts, "A wooden crate")
        T.contains(texts, "Unlocked")
        T.contains(texts, ": open", "the key that opens it")
        local card = Card.Update()
        T.eq(card:GetSpec().model, chest:GetModel(), "with the model of the container")
        world.time = world.time + 1
        Card.Update()
        T.truthy(card:IsVisible(), "it shows after a moment")
        local x1 = card:GetPos()
        chest:SetPos(server.env.Vector(60, -40, 0)) -- the container moves on the screen: the card follows
        Card.Update()
        T.truthy(card:GetPos() ~= x1, "it follows")
        -- the beam of the physics gun out: the card goes, rather than be drawn over it
        local gun = { IsValid = function() return true end, GetClass = function() return "weapon_physgun" end }
        local me = client.env.LocalPlayer()
        local active, keys = me.GetActiveWeapon, me.keys
        me.GetActiveWeapon = function() return gun end
        me.keys = { [client.env.IN_ATTACK] = true }
        Card.Update()
        T.falsy(card:IsVisible(), "hidden under the beam")
        me.keys = keys
        Card.Update()
        world.time = world.time + 1
        Card.Update()
        T.truthy(card:IsVisible(), "back when the beam is gone")
        me.GetActiveWeapon = active
        Inv.Containers.SetLocked(chest, true, ply)
        T.contains(shown(), "Locked")
        T.falsy(shown():find("Unlocked", 1, true))

        chest:SetPos(server.env.Vector(400, 0, 0))
        T.eq(shown(), "", "too far to open it: no card")
        chest:SetPos(server.env.Vector(60, 0, 0))
        ply.traceHit = nil
        T.eq(shown(), "", "not looked at")
        ply.traceHit = { entity = chest }
        Inv.Containers.SetLocked(chest, false)
        Inv.Containers.Open(ply, chest)
        world:Flush()
        T.truthy(client.env.OGP.Inventory.Window():IsVisible())
        T.eq(shown(), "", "the window is open")
    end)

    T.test("the use key closes the window of the chest it opened, and does nothing without a chest", function()
        local world, server, client, ply, Inv, chest = opened()
        local env = client.env
        T.eq(env.hook.Run("PlayerBindPress", ply, "+use", true), nil, "nothing is open")
        open(world, Inv, ply, chest)
        local window = env.OGP.UI.Windows.Get("ogp_inventory.window")
        T.truthy(window:IsOpen())
        T.eq(env.hook.Run("PlayerBindPress", ply, "+use", true), true, "the key is taken")
        world:Flush()
        T.falsy(window:IsOpen(), "closed")
        T.eq(Inv.Containers.Opened(ply), nil, "and the chest with it")
    end)

    T.test("the halo: only on the container looked at, white, or red when someone else has it open; none on one in someone's hands", function()
        local world, server, client, ply, Inv, chest = opened()
        local Card = client.env.OGP.Inventory.ContainerCard
        local function sets()
            world.time = world.time + 1 -- the list of containers is looked for again
            local h = Card.Halos()
            return #h[1][1], #h[2][1], #h[3][1]
        end
        local w, g, r = sets()
        T.eq(w + g + r, 0, "nothing looked at, nothing open")
        ply.traceHit = { entity = chest }
        w, g, r = sets()
        T.eq(w, 1, "white when looked at")
        chest:SetNW2Entity("OGPInv.User", { IsValid = function() return true end })
        w, g, r = sets()
        T.eq(r, 1, "red: looked at, and someone else has it open")
        ply.traceHit = nil
        w, g, r = sets()
        T.eq(w + g + r, 0, "not looked at: no glow, even though someone has it open (it would be seen through the walls)")
        chest:SetNW2Bool("OGPInv.Held", true)
        ply.traceHit = { entity = chest }
        w, g, r = sets()
        T.eq(w + g + r, 0, "in someone's hands: no glow")
        T.eq(Card.Target(), nil, "and no card")
    end)
end
