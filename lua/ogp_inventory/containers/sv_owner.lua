-- Who a container belongs to. A prop made in the spawn menu belongs to a player (the owner of the prop protection); an admin can give it to
--   the world (anyone may open it),
--   a job (only the players of that team open it),
--   a rank (only the players of that user group open it);
-- an admin opens any of them. A container that belongs to a player cannot be made permanent: it has to belong to the world, a job or a rank first
-- (containers/sv_permanent.lua). It is the right-click menu of the container: "Owner".
--
--   OGP.Inventory.Containers.Owner.Set(ent, "world")  (ent, "job", teamIndex)  (ent, "rank", "usergroup")  (ent, nil)   -- nil: back to the player's
--   OGP.Inventory.Containers.Owner.Get(ent)  -- kind, value

local Inventory = OGP.Inventory
local Containers = Inventory.Containers
Containers.Owner = Containers.Owner or {}
local Owner = Containers.Owner

function Owner.Get(ent) return ent.OGPOwnerKind, ent.OGPOwnerValue end

-- Gives a container to the world, a job or a rank (nil: back to the player who spawned it). Returns true, or false and why.
function Owner.Set(ent, kind, value)
    if not IsValid(ent) or not Containers.Find(ent) then return false, "that is not a container" end
    if kind == "world" then
        value = nil
    elseif kind == "job" then
        value = tonumber(value)
        if not value then return false, "give a job" end
    elseif kind == "rank" then
        if type(value) ~= "string" or value == "" then return false, "give a rank" end
    elseif kind ~= nil then
        return false, "unknown owner"
    end
    ent.OGPOwnerKind, ent.OGPOwnerValue = kind, value
    if kind and ent.CPPISetOwnerless then ent:CPPISetOwnerless(true) end -- the prop protection lets go of it
    if Containers.Permanent and Containers.Permanent.Is(ent) then
        if kind then Containers.Permanent.Update(ent) else Containers.Permanent.Set(ent, false) end
    end
    Containers.Publish(ent)
    return true
end

-- Why a player cannot open a container because of who it belongs to, or nil if they can.
function Containers.WhyOwner(ply, ent)
    local kind, value = ent.OGPOwnerKind, ent.OGPOwnerValue
    if not kind or kind == "world" then return nil end
    if ply.IsAdmin and ply:IsAdmin() then return nil end
    if kind == "job" and not (ply.Team and ply:Team() == value) then return "that belongs to another job" end
    if kind == "rank" and not (ply.GetUserGroup and ply:GetUserGroup() == value) then return "that belongs to another rank" end
    return nil
end
