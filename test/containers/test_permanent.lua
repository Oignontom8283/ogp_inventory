return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup = setupFor(Mock, root, coreRoot)

    local FILE = "ogp_inventory/permanent/gm_test.json"

    local function with()
        local world, server, client, ply, Inv = setup({ ui = true })
        world.validClasses.ogp_ct_basic = true
        local ent = server.env.ents.Create("ogp_ct_basic")
        ent:SetModel("models/x.mdl")
        ent:SetPos(server.env.Vector(60, 0, 0))
        ent:Spawn()
        local function brick(count)
            return Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = count, weight = 1 })
        end
        return world, server, ply, Inv, ent, brick
    end

    T.test("what a container holds is stored on the entity for the duplicator, and put back when a copy appears", function()
        local world, server, ply, Inv, ent, brick = with()
        local stored = {}
        server.env.duplicator = { StoreEntityModifier = function(e, name, data) stored[name] = data end }
        Inv.AddTo(Inv.Containers.Get(ent).holder, brick(7), 2)
        local data = stored.OGPInventoryContainer
        T.truthy(data, "stored at each change")
        T.eq(data.items[1].count, 7)
        T.eq(data.items[1].slot, 2)

        -- a copy: a container of the same kind that is given the stored contents
        local copy = server.env.ents.Create("ogp_ct_basic")
        copy:SetModel("models/x.mdl")
        copy:Spawn()
        T.eq(#Inv.Containers.Items(copy), 0)
        T.truthy(Inv.Containers.Restore(copy, data))
        T.eq(#Inv.Containers.Items(copy), 1)
        T.eq(Inv.Containers.Items(copy)[1].count, 7)
        T.eq(Inv.Containers.Items(copy)[1].slot, 2)
        T.eq(copy:GetNW2Int("OGPInv.Used"), 1, "and its card says so")
    end)

    T.test("a permanent container is recorded for the map, keeps its contents, and comes back after a cleanup where it was, frozen as it was", function()
        local world, server, ply, Inv, ent, brick = with()
        local P = Inv.Containers.Permanent
        ent:GetPhysicsObject():EnableMotion(false)
        ent:SetPos(server.env.Vector(10, 20, 30))
        Inv.AddTo(Inv.Containers.Get(ent).holder, brick(5), 3)
        T.truthy(P.Set(ent, true))
        T.truthy(P.Is(ent))
        T.eq(ent:GetNW2Bool("OGPInv.Permanent"), true, "the card says it")
        T.eq(#P.List(), 1)
        T.eq(P.List()[1].frozen, true)
        T.truthy(server.files[FILE], "written for the map")

        -- a cleanup removes everything
        world:Flush()
        server.env.hook.Run("EntityRemoved", ent)
        ent:Remove()
        T.eq(P.Respawn(), 1, "one comes back")
        local back
        for _, e in ipairs(server.env.ents.FindByClass("ogp_ct_basic")) do back = e end
        T.truthy(back and back ~= ent, "a new entity")
        T.eq(back:GetPos().x, 10)
        T.eq(back:GetPos().z, 30)
        T.eq(back:GetPhysicsObject():IsMotionEnabled(), false, "frozen as it was")
        T.eq(#Inv.Containers.Items(back), 1, "the contents are back")
        T.eq(Inv.Containers.Items(back)[1].count, 5)
        T.eq(Inv.Containers.Items(back)[1].slot, 3)
        T.eq(P.Respawn(), 0, "nothing more while it is there")
    end)

    T.test("a permanent container is made again after the server restarts: its record is read from the file", function()
        local world, server, ply, Inv, ent, brick = with()
        local P = Inv.Containers.Permanent
        ent:SetPos(server.env.Vector(1, 2, 3))
        Inv.AddTo(Inv.Containers.Get(ent).holder, brick(4), 1)
        P.Set(ent, true)
        server.env.hook.Run("ShutDown")

        local world2 = Mock.NewWorld(coreRoot)
        world2:AddAddon(root, "ogp_inventory")
        local server2 = world2:NewServer()
        server2.files, server2.dirs = server.files, server.dirs
        require("fakes").server(world2, server2.env)
        world2.validClasses.ogp_ct_basic = true
        server2:Boot() -- InitPostEntity runs: the container appears
        local Inv2 = server2.env.OGP.Inventory
        local found
        for _, e in ipairs(server2.env.ents.FindByClass("ogp_ct_basic")) do found = e end
        T.truthy(found, "it appeared by itself when the map started")
        T.eq(found:GetPos().x, 1)
        T.eq(#Inv2.Containers.Items(found), 1, "with what it held")
        T.eq(Inv2.Containers.Items(found)[1].count, 4)
    end)

    T.test("a container that is no longer permanent is forgotten: no record, no contents kept, not made again", function()
        local world, server, ply, Inv, ent = with()
        local P = Inv.Containers.Permanent
        P.Set(ent, true)
        T.truthy(P.Set(ent, false))
        T.falsy(P.Is(ent))
        T.eq(#P.List(), 0)
        T.eq(ent:GetNW2Bool("OGPInv.Permanent"), false)
        T.eq(P.Respawn(), 0)
        T.falsy(P.Set(server.env.ents.Create("prop_physics"), true), "a prop that is not a container cannot")
    end)

    T.test("where it comes back: at the place it was made permanent at, or where it was last frozen when the setting says so", function()
        local world, server, ply, Inv, ent = with()
        local P = Inv.Containers.Permanent
        P.Set(ent, true)
        ent:SetPos(server.env.Vector(500, 0, 0))
        server.env.hook.Run("OnPhysgunFreeze", nil, nil, ent)
        world.time = world.time + 1
        world:Flush()
        T.eq(P.List()[1].pos.x, 60, "left where it was made permanent")
        Inv.Config.permanent_moves = true
        server.env.hook.Run("OnPhysgunFreeze", nil, nil, ent)
        world:Flush()
        T.eq(P.List()[1].pos.x, 500, "it follows where it was frozen")
        ent:SetPos(server.env.Vector(7, 0, 0))
        T.truthy(P.Update(ent), "or where it is, on request")
        T.eq(P.List()[1].pos.x, 7)
    end)

    T.test("only an admin manages permanence, not even the owner of the prop, and a hook can refuse an admin", function()
        local world, server, ply, Inv, ent = with()
        local P = Inv.Containers.Permanent
        local stranger = { IsValid = function() return true end, IsAdmin = function() return false end }
        local admin = { IsValid = function() return true end, IsAdmin = function() return true end }
        T.falsy(P.CanManage(stranger, ent))
        T.truthy(P.CanManage(admin, ent))
        ent.CPPIGetOwner = function() return stranger end
        T.falsy(P.CanManage(stranger, ent), "the owner of the prop is not an admin: no")
        server.env.hook.Add("OGPInventory.CanMakePermanent", "test", function() return false end)
        T.falsy(P.CanManage(admin, ent), "a hook refuses")
    end)

    T.test("a container that belongs to a player cannot be made permanent: it goes to the world, a job or a rank first", function()
        local world, server, ply, Inv, ent = with()
        local P, Owner = Inv.Containers.Permanent, Inv.Containers.Owner
        local calls = 0
        ent.CPPIGetOwner = function() return ply end
        ent.CPPISetOwnerless = function() calls = calls + 1 end
        Inv.Containers.Get(ent); Inv.Containers.Publish(ent)
        T.eq(ent:GetNW2Bool("OGPInv.PlayerOwned"), true, "the client is told, to hide the entry")
        T.eq(ent:GetNW2String("OGPInv.Owner"), ply:Nick())
        local ok, why = P.Set(ent, true)
        T.falsy(ok)
        T.contains(why, "belongs to a player")
        T.falsy(P.Is(ent))

        T.truthy(Owner.Set(ent, "world"))
        T.eq(calls, 1, "the prop protection lets go of it")
        T.eq(ent:GetNW2String("OGPInv.Owner"), "World")
        T.eq(ent:GetNW2Bool("OGPInv.PlayerOwned"), false)
        T.truthy(P.Set(ent, true), "now it can")

        -- a job, then a rank: the record keeps it, and it is restored when the container appears again
        T.truthy(Owner.Set(ent, "job", 3))
        T.eq(ent:GetNW2String("OGPInv.Owner"), "Job: Unknown")
        server.env.hook.Run("EntityRemoved", ent)
        ent:Remove()
        T.eq(P.Respawn(), 1)
        local back
        for _, e in ipairs(server.env.ents.FindByClass("ogp_ct_basic")) do back = e end
        T.eq(back.OGPOwnerKind, "job")
        T.eq(back.OGPOwnerValue, 3)
        T.eq(back:GetNW2String("OGPInv.Owner"), "Job: Unknown")
        T.truthy(Owner.Set(back, "rank", "vip"))
        T.eq(back:GetNW2String("OGPInv.Owner"), "Rank: vip")
        T.eq(P.List()[1].ownerKind, "rank", "the record follows")
        T.eq(P.List()[1].ownerValue, "vip")

        T.falsy(Owner.Set(back, "rank", ""))
        T.falsy(Owner.Set(back, "job", "x"))
        T.falsy(Owner.Set(back, "devil", 1))
    end)

    T.test("a container of a job or of a rank is opened by that job or that rank and by admins, the world's by anyone", function()
        local world, server, ply, Inv, ent = with()
        local Owner = Inv.Containers.Owner
        function ply:Team() return self.team or 1 end
        function ply:GetUserGroup() return self.group or "user" end
        function ply:IsAdmin() return self.admin == true end
        T.truthy(Inv.Containers.Open(ply, ent), "a player's: as before")
        Inv.Containers.Close(ply)
        Owner.Set(ent, "world")
        T.truthy(Inv.Containers.Open(ply, ent))
        Inv.Containers.Close(ply)

        Owner.Set(ent, "job", 2)
        local ok, why = Inv.Containers.Open(ply, ent)
        T.falsy(ok)
        T.eq(why, "that belongs to another job")
        ply.team = 2
        T.truthy(Inv.Containers.Open(ply, ent), "the job")
        Inv.Containers.Close(ply)
        ply.team, ply.admin = 1, true
        T.truthy(Inv.Containers.Open(ply, ent), "an admin")
        Inv.Containers.Close(ply)
        ply.admin = false

        Owner.Set(ent, "rank", "vip")
        local ok2, why2 = Inv.Containers.Open(ply, ent)
        T.falsy(ok2)
        T.eq(why2, "that belongs to another rank")
        ply.group = "vip"
        T.truthy(Inv.Containers.Open(ply, ent), "the rank")
        Inv.Containers.Close(ply)

        Owner.Set(ent, nil)
        T.eq(ent.OGPOwnerKind, nil, "back to the player")
    end)

    T.test("a copy of a permanent container made by the duplicator is a new container: no shared contents, not permanent, the player's", function()
        local world, server, ply, Inv, ent, brick = with()
        local P = Inv.Containers.Permanent
        Inv.Containers.Owner.Set(ent, "world")
        Inv.AddTo(Inv.Containers.Get(ent).holder, brick(5), 1)
        P.Set(ent, true)
        -- the duplicator: a new entity, then the fields of the copied one merged onto it
        local copy = server.env.ents.Create("ogp_ct_basic")
        copy:SetModel("models/x.mdl")
        copy:Spawn()
        Inv.Containers.Get(copy)
        for _, field in ipairs({ "OGPContainerKey", "OGPPermanentId", "OGPPermanent", "OGPOwnerKind", "OGPOwnerValue" }) do copy[field] = ent[field] end
        T.truthy(P.Is(copy), "before: it passes for the permanent one")
        Inv.Containers.ForgetCopy(copy)
        T.falsy(P.Is(copy))
        T.eq(copy.OGPContainerKey, nil)
        T.eq(copy.OGPOwnerKind, nil)
        T.eq(copy:GetNW2Bool("OGPInv.Permanent"), false)
        Inv.AddTo(Inv.Containers.Get(copy).holder, brick(2), 3)
        Inv.Containers.SaveAll()
        T.eq(#Inv.Containers.Items(ent), 1, "the original holds what it held")
        T.eq(Inv.Containers.Items(ent)[1].count, 5)
        T.truthy(P.Is(ent), "and is still the permanent one")
    end)
end
