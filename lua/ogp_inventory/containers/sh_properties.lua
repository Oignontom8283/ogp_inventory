-- The right-click (context menu) entries of a container, for admins only:
--   "Make permanent" / "Remove permanence" / "Save position here" (a container that belongs to a player cannot be made permanent),
--   "Owner": the world, a job or a rank (the container stops belonging to the player who spawned it).
-- The client shows them according to what the server says about the entity (OGPInv.* values); the server checks that the player is an admin
-- (Containers.Permanent.CanManage) and does it.

local Inventory = OGP.Inventory
local Containers = Inventory.Containers

if not (properties and properties.Add) then return end

local function isChest(ent) return IsValid(ent) and ent.GetNW2Bool ~= nil and ent:GetNW2Bool("OGPInv.Chest", false) end
local function isAdmin(ply) return IsValid(ply) and ply.IsAdmin ~= nil and ply:IsAdmin() end

local function property(name, label, order, icon, filter, run)
    properties.Add(name, {
        MenuLabel = label, Order = order, MenuIcon = icon,
        Filter = function(_, ent, ply) return isChest(ent) and isAdmin(ply) and filter(ent) end,
        Action = function(self, ent)
            self:MsgStart()
            net.WriteEntity(ent)
            self:MsgEnd()
        end,
        Receive = function(self, _, ply)
            local ent = net.ReadEntity()
            local Permanent = Containers.Permanent
            if not Permanent or not self:Filter(ent, ply) or not Permanent.CanManage(ply, ent) then return end
            local ok, why = run(Permanent, ent)
            if ok == false and why and Inventory.Reply then Inventory.Reply(ply, false, why) end
        end,
    })
end

property("ogp_container_permanent", "Make permanent", 1900, "icon16/lock.png",
    function(ent) return not ent:GetNW2Bool("OGPInv.Permanent", false) and not ent:GetNW2Bool("OGPInv.PlayerOwned", false) end,
    function(P, ent) return P.Set(ent, true) end)
property("ogp_container_forget", "Remove permanence", 1901, "icon16/lock_open.png",
    function(ent) return ent:GetNW2Bool("OGPInv.Permanent", false) end,
    function(P, ent) return P.Set(ent, false) end)
property("ogp_container_here", "Save position here", 1902, "icon16/pin.png",
    function(ent) return ent:GetNW2Bool("OGPInv.Permanent", false) end,
    function(P, ent) return P.Update(ent) end)

-- The owner: a submenu on the client (the world, a job, a rank), the choice goes to the server as a kind and a value.
local function ranks()
    local list = {}
    if CAMI and CAMI.GetUsergroups then
        for name in pairs(CAMI.GetUsergroups()) do list[#list + 1] = name end
    end
    if #list == 0 then list = { "user", "admin", "superadmin" } end
    table.sort(list)
    return list
end

properties.Add("ogp_container_owner", {
    MenuLabel = "Owner", Order = 1899, MenuIcon = "icon16/user.png",
    Filter = function(_, ent, ply) return isChest(ent) and isAdmin(ply) end,
    MenuOpen = function(self, option, ent)
        local menu = option:AddSubMenu()
        local function choose(kind, value)
            self:MsgStart()
            net.WriteEntity(ent)
            net.WriteString(kind)
            net.WriteString(tostring(value or ""))
            self:MsgEnd()
        end
        menu:AddOption("The world", function() choose("world") end):SetIcon("icon16/world.png")
        local jobs = menu:AddSubMenu("A job")
        local teams = team and team.GetAllTeams and team.GetAllTeams() or {}
        local ids = {}
        for id in pairs(teams) do if id >= 1 and id < 1000 then ids[#ids + 1] = id end end
        table.sort(ids)
        for _, id in ipairs(ids) do jobs:AddOption(team.GetName(id), function() choose("job", id) end) end
        local group = menu:AddSubMenu("A rank")
        for _, name in ipairs(ranks()) do group:AddOption(name, function() choose("rank", name) end) end
    end,
    Action = function() end,
    Receive = function(self, _, ply)
        local ent = net.ReadEntity()
        local kind, value = net.ReadString(), net.ReadString()
        local Permanent = Containers.Permanent
        if not Permanent or not self:Filter(ent, ply) or not Permanent.CanManage(ply, ent) then return end
        local ok, why = Containers.Owner.Set(ent, kind, value)
        if not ok and why and Inventory.Reply then Inventory.Reply(ply, false, why) end
    end,
})
