-- The right-click (context menu) entries of a container: "Make permanent", "Remove permanence", "Save position here". The client shows them
-- according to what the server says about the entity (OGPInv.* values); the server checks who may (Containers.Permanent.CanManage) and does it.

local Inventory = OGP.Inventory
local Containers = Inventory.Containers

if not (properties and properties.Add) then return end

local function property(name, label, order, icon, filter, run)
    properties.Add(name, {
        MenuLabel = label, Order = order, MenuIcon = icon,
        Filter = function(_, ent, ply)
            return IsValid(ent) and ent.GetNW2Bool ~= nil and ent:GetNW2Bool("OGPInv.Chest", false) and filter(ent:GetNW2Bool("OGPInv.Permanent", false))
        end,
        Action = function(self, ent)
            self:MsgStart()
            net.WriteEntity(ent)
            self:MsgEnd()
        end,
        Receive = function(self, _, ply)
            local ent = net.ReadEntity()
            local Permanent = Containers.Permanent
            if not Permanent or not self:Filter(ent, ply) or not Permanent.CanManage(ply, ent) then return end
            run(Permanent, ent)
        end,
    })
end

property("ogp_container_permanent", "Make permanent", 1900, "icon16/lock.png", function(on) return not on end, function(P, ent) P.Set(ent, true) end)
property("ogp_container_forget", "Remove permanence", 1901, "icon16/lock_open.png", function(on) return on end, function(P, ent) P.Set(ent, false) end)
property("ogp_container_here", "Save position here", 1902, "icon16/pin.png", function(on) return on end, function(P, ent) P.Update(ent) end)
