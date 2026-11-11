-- The card of a container in the world, as the Supply Storage Mod draws it: looking at one (close enough to open it), a plate at its center says
-- its name, whose it is, how full it is, what it is, and whether it is locked; its outline glows (white when looked at, red when someone else has
-- it open, green when it is yours). What it says is set on the entity by the server (containers/sv_containers.lua, publish). Not shown while the
-- inventory window is open.

local Inventory = OGP.Inventory
Inventory.ContainerCard = Inventory.ContainerCard or {}
local Card = Inventory.ContainerCard

local LOOK = 4096
local WIDTH = 205 -- the room of the words, as the mod has it
local TITLE, SMALL = "TargetID", "HudSelectionText"

local WHITE, GRAY = Color(230, 230, 230), Color(150, 150, 150)
local PINK, YELLOW, CYAN, GREEN = Color(250, 0, 250), Color(250, 250, 50), Color(50, 250, 250), Color(50, 250, 50)
local OUTER, INNER = Color(30, 30, 30), Color(60, 60, 60)

-- The chest the player looks at, close enough to open it. nil: none.
function Card.Target()
    local ply = LocalPlayer()
    if not IsValid(ply) then return nil end
    local eye = ply:EyePos()
    local tr = util.TraceLine({ start = eye, endpos = eye + ply:GetAimVector() * LOOK, filter = ply })
    local ent = tr and tr.Entity
    if not IsValid(ent) or not ent.GetNW2Bool or not ent:GetNW2Bool("OGPInv.Chest", false) then return nil end
    if Inventory.Containers.DistanceTo(ply, ent) > ent:GetNW2Int("OGPInv.Reach", 150) then return nil end
    return ent
end

-- What the card of a chest says.
function Card.Spec(ent)
    local ownerName = ent:GetNW2String("OGPInv.Owner", "")
    return {
        title = ent:GetNW2String("OGPInv.Name", "Chest"),
        owner = ownerName ~= "" and ownerName or nil,
        used = ent:GetNW2Int("OGPInv.Used", 0),
        cells = math.max(1, ent:GetNW2Int("OGPInv.Cells", 1)),
        description = ent:GetNW2String("OGPInv.Desc", ""),
        locked = ent:GetNW2Bool("OGPInv.Locked", false),
        noInput = ent:GetNW2Bool("OGPInv.NoInput", false),
        consumable = ent:GetNW2Bool("OGPInv.Consumable", false),
        permanent = ent:GetNW2Bool("OGPInv.Permanent", false),
    }
end

local function windowOpen()
    local window = Inventory.Window and Inventory.Window()
    return IsValid(window) and window:IsVisible()
end

-- The lines of a card: { text, font, color }, a blank line being { "" }.
function Card.Lines(spec)
    local lines = { { spec.title, TITLE, WHITE } }
    if spec.owner then lines[#lines + 1] = { "Owner: " .. spec.owner, SMALL, GRAY } end
    lines[#lines + 1] = { "Storage: " .. spec.used .. "/" .. spec.cells, SMALL, GRAY }
    if spec.permanent then lines[#lines + 1] = { "Permanent", SMALL, GRAY } end
    lines[#lines + 1] = { "" }
    if spec.description ~= "" then
        surface.SetFont(SMALL)
        local measure = function(text) return (surface.GetTextSize(text)) end
        for _, line in ipairs(Inventory.Fit.Wrap(spec.description, nil, WIDTH, 6, measure)) do lines[#lines + 1] = { line, SMALL, WHITE } end
    end
    if spec.consumable then
        lines[#lines + 1] = { "" }
        lines[#lines + 1] = { "Consumable", SMALL, PINK }
    elseif spec.noInput then
        lines[#lines + 1] = { "" }
        lines[#lines + 1] = { "No Input", SMALL, YELLOW }
    else
        lines[#lines + 1] = { "" }
    end
    lines[#lines + 1] = spec.locked and { "Locked", SMALL, CYAN } or { "Unlocked", SMALL, GREEN }
    return lines
end

-- Draws the card of `spec` with its words starting at x, y (the plate is a little larger, as in the mod). Returns its rectangle.
function Card.Draw(spec, x, y)
    local lines = Card.Lines(spec)
    local height = 0
    for _, line in ipairs(lines) do
        surface.SetFont(line[2] or SMALL)
        local _, h = surface.GetTextSize("A")
        line.h = h
        height = height + h
    end
    draw.RoundedBoxEx(12, x - 8, y - 8, 210, height + 18, OUTER, true, false, false, true)
    draw.RoundedBoxEx(12, x - 6, y - 6, 206, height + 14, INNER, true, false, false, true)
    local cy = y
    for _, line in ipairs(lines) do
        if line[1] ~= "" then draw.SimpleText(line[1], line[2], x, cy, line[3], TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP) end
        cy = cy + line.h
    end
    return { x = x - 8, y = y - 8, w = 210, h = height + 18 }
end

hook.Add("HUDPaint", "OGPInventory.ContainerCard", function()
    if windowOpen() then return end
    local ent = Card.Target()
    if not ent then return end
    local screen = ent:WorldSpaceCenter():ToScreen()
    if not screen or screen.visible == false then return end
    local ok, err = pcall(Card.Draw, Card.Spec(ent), math.Round(screen.x), math.Round(screen.y))
    if not ok then ErrorNoHalt("[OGP Inventory] the card of a chest failed: " .. tostring(err) .. "\n") end
end)

-- The containers in the world (any class: the server marks them OGPInv.Chest), looked for again twice a second rather than at every frame.
local known, nextLook = {}, 0
function Card.Containers()
    local now = SysTime()
    if now >= nextLook then
        nextLook = now + 0.5
        known = {}
        for _, ent in ipairs(ents.GetAll()) do
            if IsValid(ent) and ent.GetNW2Bool and ent:GetNW2Bool("OGPInv.Chest", false) then known[#known + 1] = ent end
        end
    end
    return known
end

local HALO_LOOKED, HALO_MINE, HALO_TAKEN = Color(255, 255, 255), Color(0, 255, 0), Color(255, 0, 0)

-- The glow, as the mod has it: white on the container looked at, red on one that someone else has open, green on the one the player has open.
-- Returns the lists given to halo.Add (for the tests).
function Card.Halos()
    local ply = LocalPlayer()
    if not IsValid(ply) then return {} end
    local looked = (not windowOpen()) and Card.Target() or nil
    local white, green, red = {}, {}, {}
    for _, ent in ipairs(Card.Containers()) do
        if IsValid(ent) then
            local user = ent.GetNW2Entity and ent:GetNW2Entity("OGPInv.User")
            if IsValid(user) then
                if user == ply then green[#green + 1] = ent else red[#red + 1] = ent end
            elseif ent == looked then
                white[#white + 1] = ent
            end
        end
    end
    return { { white, HALO_LOOKED }, { green, HALO_MINE }, { red, HALO_TAKEN } }
end

hook.Add("PreDrawHalos", "OGPInventory.ContainerHalo", function()
    if not (halo and halo.Add) then return end
    for _, set in ipairs(Card.Halos()) do
        if #set[1] > 0 then halo.Add(set[1], set[2], 2, 2, 1, true, true) end
    end
end)

-- The key that opened a chest closes it: the use key, with the window open on one.
hook.Add("PlayerBindPress", "OGPInventory.ContainerUseKey", function(_, bind, pressed)
    if not pressed or type(bind) ~= "string" or not string.find(bind, "+use", 1, true) then return end
    local Client = Inventory.Client
    if not (Client and Client.GetState().container) or not windowOpen() then return end
    if Inventory.Display and Inventory.Display.Close then Inventory.Display.Close() end
    return true
end)
