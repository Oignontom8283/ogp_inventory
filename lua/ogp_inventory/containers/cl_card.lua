-- The card of a container in the world: looking at one (close enough to open it), the card of the inventory (display/cl_card.lua: a head with
-- the model and the name, a line, figures, tags, the key at the foot) tells about it, beside it. The card is drawn in the world, standing next
-- to the container and turned to the player, as big on the screen as it would be on a HUD: before the see-through things of the world, so that
-- the beam of the physics gun and the like are drawn over it where they are in front of it (a panel of the HUD is over everything). Its outline
-- glows (white when looked at, red when someone else has it open, green when it is yours). What it says is set on the entity by the server
-- (containers/sv_containers.lua, publish). Not shown while the inventory window is open. Without OGP UI, a plain plate is drawn instead.

local Inventory = OGP.Inventory
Inventory.ContainerCard = Inventory.ContainerCard or {}
local Card = Inventory.ContainerCard

local LOOK = 4096
local WIDTH = 205 -- the room of the words, as the mod has it
local TITLE, SMALL = "TargetID", "HudSelectionText"

local WHITE, GRAY = Color(230, 230, 230), Color(150, 150, 150)
local PINK, YELLOW, CYAN, GREEN = Color(250, 0, 250), Color(250, 250, 50), Color(50, 250, 250), Color(50, 250, 50)
local OUTER, INNER = Color(30, 30, 30), Color(60, 60, 60)

-- The type of a container of this addon (its entity says it on the client too), nil for anything else.
local function typeOf(ent)
    local id = ent.OGPContainerType
    local Types = Inventory.Containers and Inventory.Containers.Types
    return id and Types and Types.Get and Types.Get(id) or nil
end

-- Is this a container? The server says so on the entity (OGPInv.Chest); a container of this addon is one by its class even before what the
-- server set on it has come (a value set as the entity is made can come late, or not at all, to a client).
function Card.IsContainer(ent)
    if not IsValid(ent) or not ent.GetNW2Bool then return false end
    return ent:GetNW2Bool("OGPInv.Chest", false) or typeOf(ent) ~= nil
end

-- The chest the player looks at, close enough to open it. nil: none.
function Card.Target()
    local ply = LocalPlayer()
    if not IsValid(ply) then return nil end
    local eye = ply:EyePos()
    local tr = util.TraceLine({ start = eye, endpos = eye + ply:GetAimVector() * LOOK, filter = ply })
    local ent = tr and tr.Entity
    if not Card.IsContainer(ent) then return nil end
    if Inventory.Containers.DistanceTo(ply, ent) > ent:GetNW2Int("OGPInv.Reach", 150) then return nil end
    return ent
end

-- What the card of a chest says: what the server set on it, else what its type says.
function Card.Spec(ent)
    local ownerName = ent:GetNW2String("OGPInv.Owner", "")
    local def = typeOf(ent) or {}
    local name, desc = ent:GetNW2String("OGPInv.Name", ""), ent:GetNW2String("OGPInv.Desc", "")
    return {
        title = name ~= "" and name or def.name or "Chest",
        owner = ownerName ~= "" and ownerName or nil,
        used = ent:GetNW2Int("OGPInv.Used", 0),
        cells = math.max(1, ent:GetNW2Int("OGPInv.Cells", 0) > 0 and ent:GetNW2Int("OGPInv.Cells", 1) or (tonumber(def.cells) or 1)),
        description = desc ~= "" and desc or def.description or "",
        locked = ent:GetNW2Bool("OGPInv.Locked", false),
        noInput = ent:GetNW2Bool("OGPInv.NoInput", false),
        consumable = ent:GetNW2Bool("OGPInv.Consumable", false),
        permanent = ent:GetNW2Bool("OGPInv.Permanent", false),
        model = ent:GetModel(),
    }
end

-- What the card of the inventory says about a container (the same card as an item's).
function Card.CardSpec(ent)
    local spec = Card.Spec(ent)
    local stats = { { "Storage", spec.used .. "/" .. spec.cells } }
    local tags = { spec.locked and { "Locked", "danger" } or { "Unlocked", "success" } }
    if spec.permanent then tags[#tags + 1] = { "Permanent", "accent" } end
    if spec.noInput then tags[#tags + 1] = { "Take only", "warning" } end
    if spec.consumable then tags[#tags + 1] = { "Consumable", "warning" } end
    local key = input and input.LookupBinding and input.LookupBinding("+use") or "E"
    return {
        key = table.concat({ ent:EntIndex(), spec.title, tostring(spec.owner), spec.used, spec.cells, tostring(spec.locked), tostring(spec.permanent) }, "|"),
        title = spec.title, subtitle = spec.owner and ("Owner: " .. spec.owner) or "Container", accent = "success", model = spec.model,
        description = spec.description ~= "" and spec.description or nil, stats = stats, tags = tags,
        hints = { string.upper(tostring(key or "E")) .. ": open" },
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

-- The card of the inventory, made once (nil without OGP UI). It is painted by hand, in the world.
local card
local function theCard()
    if IsValid(card) then return card end
    local ui = OGP.UI
    if not (ui and ui.Components and ui.Create) then return nil end
    if Inventory.DefineCard and not ui.Components.Exists("InventoryCard") then Inventory.DefineCard(ui) end
    if not ui.Components.Exists("InventoryCard") then return nil end
    card = ui.Create("InventoryCard")
    if card.SetDrawOnTop then card:SetDrawOnTop(false) end
    card:SetPaintedManually(true)
    return card
end

-- The aim slips off a container for an instant (an edge, a gap, an open lid): the card stays that long rather than going and coming back
-- (each time it comes back it waits before it shows, and would never show).
local GRACE = 0.3
local lastSeen, looked = 0, nil

-- Shows (or hides) the card of the container looked at. Returns the card when it tells about one.
function Card.Update()
    local c = theCard()
    if not c then return nil end
    local now = SysTime()
    local ent = (not windowOpen()) and Card.Target() or nil
    if not ent then
        if c:GetSpec() and now - lastSeen > GRACE then
            c:Hide()
            looked = nil
        end
        if c:GetSpec() then c:Tick() end
        return nil
    end
    lastSeen, looked = now, ent
    c:Show(vgui.GetWorldPanel(), Card.CardSpec(ent), nil)
    c:SetPos(0, 0)
    c:Tick()
    return c
end

-- Where the card stands: { position of its top left corner, angles, units a pixel of it is }. Beside the container (on the right of it for the
-- player), as high as the middle of it, upright and turned to the player; a pixel of it is a pixel of the screen (more of them the farther).
function Card.Placement(ent, tall)
    local eye, center = EyePos(), ent:WorldSpaceCenter()
    local ply = LocalPlayer()
    local fov = IsValid(ply) and ply.GetFOV and ply:GetFOV() or 90
    local ang = Angle(0, EyeAngles().y - 90, 90)
    local scale = math.max(0.01, eye:Distance(center) * math.tan(math.rad(fov / 2)) * 1.5 / math.max(1, ScrH()))
    local pos = center + ang:Forward() * (ent:BoundingRadius() * 0.6 + 4) + Vector(0, 0, tall * scale / 2)
    return pos, ang, scale
end

-- Draws the card in the world (before the see-through things: see the top of the file).
function Card.Draw3D()
    if not (IsValid(card) and card:IsVisible() and card:GetSpec() and IsValid(looked)) then return end
    local pos, ang, scale = Card.Placement(looked, card:GetTall())
    cam.Start3D2D(pos, ang, scale)
    card:PaintManual()
    cam.End3D2D()
end

hook.Add("Think", "OGPInventory.ContainerCard", function() Card.Update() end)
hook.Add("PostDrawOpaqueRenderables", "OGPInventory.ContainerCard", function(depth, skybox)
    if depth or skybox then return end
    Card.Draw3D()
end)

-- Without OGP UI: a plain plate at the center of the container.
hook.Add("HUDPaint", "OGPInventory.ContainerCard", function()
    if theCard() or windowOpen() then return end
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
            if Card.IsContainer(ent) then known[#known + 1] = ent end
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
