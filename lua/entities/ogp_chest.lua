-- The chest that comes with OGP Inventory: a crate that has an inventory of its own (see lua/ogp_inventory/containers/). Admins spawn it from the
-- spawn menu; a player opens it with the use key. Its size is the setting container_cells.

AddCSLuaFile()

ENT.Type = "anim"
ENT.Base = "base_anim"
ENT.PrintName = "OGP Chest"
ENT.Category = "OGP Inventory"
ENT.Spawnable = false -- replaced by the containers of the addon (ogp_ct_*); kept so that the chests that exist still work
ENT.AdminOnly = true

function ENT:Initialize()
    if not SERVER then return end
    self:SetModel("models/props_junk/wood_crate001a.mdl")
    self:PhysicsInit(SOLID_VPHYSICS)
    self:SetMoveType(MOVETYPE_VPHYSICS)
    self:SetSolid(SOLID_VPHYSICS)
    self:SetUseType(SIMPLE_USE)
    local phys = self:GetPhysicsObject()
    if IsValid(phys) then phys:Wake() end
end
