-- The card of a chest in the world: looking at one (close enough to open it), a card over it says its name, whose it is, how full it is, what it
-- is, and whether it is locked. What it says is set on the entity by the server (containers/sv_containers.lua, publish); it is drawn with the
-- inventory's own look (display/cl_skin.lua). Not shown while the inventory window is open.

local Inventory = OGP.Inventory
Inventory.ContainerCard = Inventory.ContainerCard or {}
local Card = Inventory.ContainerCard

local LOOK = 4096

-- The chest the player looks at, close enough to open it. nil: none.
function Card.Target()
    local ply = LocalPlayer()
    if not IsValid(ply) then return nil end
    local eye = ply:EyePos()
    local tr = util.TraceLine({ start = eye, endpos = eye + ply:GetAimVector() * LOOK, filter = ply })
    local ent = tr and tr.Entity
    if not IsValid(ent) or not ent.GetNW2Bool or not ent:GetNW2Bool("OGPInv.Chest", false) then return nil end
    if ply:GetPos():Distance(ent:GetPos()) > ent:GetNW2Int("OGPInv.Reach", 150) then return nil end
    return ent
end

-- What the card of a chest says.
function Card.Spec(ent)
    local owner = ent.CPPIGetOwner and ent:CPPIGetOwner()
    local ownerName = (IsValid(owner) and owner.Nick) and owner:Nick() or ent:GetNW2String("OGPInv.Owner", "")
    return {
        title = ent:GetNW2String("OGPInv.Name", "Chest"),
        owner = ownerName ~= "" and ownerName or nil,
        used = ent:GetNW2Int("OGPInv.Used", 0),
        cells = math.max(1, ent:GetNW2Int("OGPInv.Cells", 1)),
        description = ent:GetNW2String("OGPInv.Desc", ""),
        locked = ent:GetNW2Bool("OGPInv.Locked", false),
    }
end

local function windowOpen()
    local window = Inventory.Window and Inventory.Window()
    return IsValid(window) and window:IsVisible()
end

-- Draws the card of `spec` with its bottom middle at x, y (kept on the screen). Returns its rectangle.
function Card.Draw(spec, x, y)
    local Skin, Fit = Inventory.Skin, Inventory.Fit
    if not Skin or not Fit then return nil end
    local P = Skin.Palette
    local function px(n) return math.max(1, math.floor(n * Fit.ScreenScale() + 0.5)) end
    local w, pad = px(240), px(12)
    local titleFont, lineFont, valueFont = Skin.Font(px(15.5), 700), Skin.Font(px(11.5), 500), Skin.Font(px(12), 700)
    local tagFont = Skin.Font(px(9), 700)
    local lines = {}
    if spec.description ~= "" then
        lines = Fit.Wrap(spec.description, nil, w - 2 * pad, 3, function(t) return (Skin.Measure(lineFont, t)) end)
    end
    local h = px(14) + px(20) + (spec.owner and px(16) or 0) + px(10) + px(20) + px(8) + #lines * px(16) + (#lines > 0 and px(8) or 0) + px(16) + px(12)
    local left = math.max(0, math.min(math.floor(x - w / 2), ScrW() - w))
    local top = math.max(0, math.min(math.floor(y - h), ScrH() - h))

    Skin.Plate(left, top, w, h, px(8), P.panel, P.edge, 2)
    draw.RoundedBoxEx(px(6), left + 2, top + 2, w - 4, px(3), P.success, true, true, false, false)
    local cy = top + px(14)
    Skin.Text(Skin.Fit(spec.title, titleFont, w - 2 * pad), titleFont, left + pad, cy + px(10), P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
    cy = cy + px(20)
    if spec.owner then
        Skin.Text(Skin.Fit("Owner: " .. spec.owner, lineFont, w - 2 * pad), lineFont, left + pad, cy + px(8), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
        cy = cy + px(16)
    end
    cy = cy + px(10)
    -- how full: the words, then a bar
    local storage = spec.used .. "/" .. spec.cells
    Skin.Text("Storage", lineFont, left + pad, cy + px(7), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
    Skin.Text(storage, valueFont, left + w - pad, cy + px(7), P.text, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER, true)
    local barY, barW, barH = cy + px(15), w - 2 * pad, px(4)
    draw.RoundedBox(math.floor(barH / 2), left + pad, barY, barW, barH, P.well)
    local fill = math.floor(barW * math.min(1, spec.used / spec.cells))
    if fill > 0 then draw.RoundedBox(math.floor(barH / 2), left + pad, barY, math.max(barH, fill), barH, spec.used >= spec.cells and P.warning or P.success) end
    cy = cy + px(20) + px(8)
    for i, line in ipairs(lines) do
        Skin.Text(line, lineFont, left + pad, cy + (i - 1) * px(16) + px(8), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
    end
    if #lines > 0 then cy = cy + #lines * px(16) + px(8) end
    -- locked or not
    local word = spec.locked and "LOCKED" or "UNLOCKED"
    local c = spec.locked and P.danger or P.success
    local tw = Skin.Measure(tagFont, word) + px(14)
    draw.RoundedBox(px(3), left + pad, cy, tw, px(16), P.head)
    surface.SetDrawColor(c.r, c.g, c.b, 255)
    surface.DrawRect(left + pad, cy, 2, px(16))
    Skin.Text(word, tagFont, left + pad + tw / 2 + 1, cy + px(8), c, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
    return { x = left, y = top, w = w, h = h }
end

hook.Add("HUDPaint", "OGPInventory.ContainerCard", function()
    if windowOpen() then return end
    local ent = Card.Target()
    if not ent then return end
    local top = ent:GetPos() + Vector(0, 0, ent:OBBMaxs().z + 8)
    local screen = top:ToScreen()
    if not screen or screen.visible == false then return end
    local ok, err = pcall(Card.Draw, Card.Spec(ent), screen.x, screen.y - 6)
    if not ok then ErrorNoHalt("[OGP Inventory] the card of a chest failed: " .. tostring(err) .. "\n") end
end)
