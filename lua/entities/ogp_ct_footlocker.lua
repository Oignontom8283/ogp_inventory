-- A container of OGP Inventory: what it is (name, model, size, sounds, rules) is described in lua/ogp_inventory/containers/sh_types.lua.

AddCSLuaFile()

local Types = OGP and OGP.Inventory and OGP.Inventory.Containers and OGP.Inventory.Containers.Types
if Types then
    Types.Entity(ENT, "footlocker")
else -- OGP Core or OGP Inventory did not load: the entity is not offered
    ENT.Type, ENT.Base, ENT.Spawnable = "anim", "base_anim", false
end
