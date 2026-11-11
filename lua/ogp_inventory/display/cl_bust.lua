-- The head and shoulders of a player (or of any model with a head), in a small square: the picture of whose inventory it is, in the block of
-- information over it. It is the game's model panel, with the camera put at the head and no turning.
--
--   local bust = OGP.UI.Create("InventoryBust", parent, { Size = { 36, 36 } })
--   bust:SetPlayer(LocalPlayer())

local Inventory = OGP.Inventory

function Inventory.DefineBust(ui)
    if ui.Components.Exists("InventoryBust") then return end
    local Components = ui.Components
    local function native() return vgui.GetControlTable("DModelPanel") end

    Components.Register("InventoryBust", {
        vguiBase = "DModelPanel",

        Init = function(self)
            self:SetMouseInputEnabled(false)
            self:SetFOV(34)
        end,

        -- Shows the model of a player; nothing is done again while the model is the same.
        SetPlayer = function(self, ply)
            if not IsValid(ply) then return end
            local model = ply:GetModel()
            if type(model) ~= "string" or model == "" or model == self._model then return end
            self._model = model
            native().SetModel(self, model)
            self:_Aim()
        end,

        -- The camera in front of the head: at the bone of the head when the model has one, else near the top of what it measures.
        _Aim = function(self)
            local entity = self:GetEntity()
            if not IsValid(entity) then return end
            local pos
            local bone = entity.LookupBone and entity:LookupBone("ValveBiped.Bip01_Head1")
            if bone and bone >= 0 and entity.GetBonePosition then pos = entity:GetBonePosition(bone) end
            if not pos or (pos.x == 0 and pos.y == 0 and pos.z == 0) then
                local mins, maxs = entity:GetRenderBounds()
                pos = Vector((mins.x + maxs.x) / 2, (mins.y + maxs.y) / 2, mins.z + (maxs.z - mins.z) * 0.88)
            end
            self:SetLookAt(Vector(pos.x, pos.y, pos.z - 1))
            self:SetCamPos(Vector(pos.x + 27, pos.y, pos.z + 1))
        end,

        -- It does not turn and does not play its animation: a picture.
        LayoutEntity = function(self, entity) end,
    })
end
