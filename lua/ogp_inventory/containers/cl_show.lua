-- What a container shows of what it holds. The server puts the models of its contents on the entity (OGPInv.Shown, in the order of its cells);
-- this draws them, on every client, as models of their own:
--
--   show = "table"  arranged on top, as things set out on a table: in rows, a little turned, each as big as its place allows
--   show = "heap"   thrown in anyhow, in a heap in an open container (the plastic crate) (def.showDepth: how deep in it they lie, 0 on top of it, 1 at its base)
--
-- Where each one goes is worked out once, from the box of the container and the position of the thing in the list (Show.Layout, no randomness
-- that changes from one frame to the next), in the space of the container: it moves with it.

local Inventory = OGP.Inventory
Inventory.Containers = Inventory.Containers or {}
local Containers = Inventory.Containers
Containers.Show = Containers.Show or {}
local Show = Containers.Show

local TABLE_FIT, TABLE_FIT_ONE, HEAP_FIT = 22, 30, 18

-- The same numbers for the same seed, always.
local function random(seed)
    local state = math.floor(math.abs(seed)) % 2147483646 + 1
    return function()
        state = (state * 48271) % 2147483647
        return state / 2147483647
    end
end

-- The models in the string the server sets (separated by "|").
function Show.Parse(text)
    local list = {}
    for model in string.gmatch(tostring(text or ""), "[^|]+") do list[#list + 1] = model end
    return list
end

-- Where `count` things go on a container whose box is mins..maxs (in its own space): a list of { x, y, z, pitch, yaw, roll, fit } (fit: the
-- biggest side a thing may have there, in units).
function Show.Layout(kind, count, mins, maxs, depth, seed)
    local places = {}
    if count < 1 then return places end
    local width, length, height = maxs.x - mins.x, maxs.y - mins.y, maxs.z - mins.z
    local cx, cy = (mins.x + maxs.x) / 2, (mins.y + maxs.y) / 2
    if kind == "table" then
        -- rows over the top: as many columns as make the places the squarest, the last row in the middle
        local w, l = math.max(1, width * 0.8), math.max(1, length * 0.8)
        local columns = math.max(1, math.min(count, math.ceil(math.sqrt(count * w / l))))
        local rows = math.ceil(count / columns)
        local cw, cl = w / columns, l / rows
        local fit = math.min(count == 1 and TABLE_FIT_ONE or TABLE_FIT, math.min(cw, cl) * 0.85)
        for i = 1, count do
            local row, column = math.floor((i - 1) / columns), (i - 1) % columns
            local inRow = (row == rows - 1) and (count - row * columns) or columns
            places[i] = {
                x = cx - w / 2 + cw * (column + 0.5) + (columns - inRow) * cw / 2,
                y = cy - l / 2 + cl * (row + 0.5),
                z = maxs.z, pitch = 0, yaw = ((i * 37) % 61) - 30, roll = 0, fit = fit,
            }
        end
    else
        -- a heap: anywhere over the opening, any way up, a little higher the more there are
        local roll = random(seed or 1)
        local w, l = math.max(1, width * 0.55), math.max(1, length * 0.55)
        local fit = math.min(HEAP_FIT, math.min(width, length) * 0.5)
        local z = maxs.z - (depth or 0) * height
        for i = 1, count do
            places[i] = {
                x = cx + (roll() - 0.5) * w, y = cy + (roll() - 0.5) * l, z = z + ((i - 1) % 4) * 1.5,
                pitch = (roll() - 0.5) * 50, yaw = roll() * 360, roll = (roll() - 0.5) * 50, fit = fit,
            }
        end
    end
    return places
end

-- The models made for a container, kept on it: { key = the string they were made from, models = { { model = panel, place, scale, lift } } }
local function discard(state)
    for _, shown in ipairs(state and state.models or {}) do
        if IsValid(shown.model) then shown.model:Remove() end
    end
end

function Show.Clear(ent)
    discard(ent.OGPShowState)
    ent.OGPShowState = nil
end

local function build(ent, def, text)
    local state = { key = text, models = {} }
    local list = {}
    for _, name in ipairs(Show.Parse(text)) do
        if util.IsValidModel(name) then list[#list + 1] = name end
    end
    local places = Show.Layout(def.show, #list, ent:OBBMins(), ent:OBBMaxs(), def.showDepth, ent:EntIndex())
    for i, name in ipairs(list) do
        local model = ClientsideModel(name, RENDERGROUP_OPAQUE)
        if IsValid(model) then
            model:SetNoDraw(true)
            local size = model:OBBMaxs() - model:OBBMins()
            local biggest = math.max(size.x, size.y, size.z, 1)
            local scale = math.min(1, places[i].fit / biggest)
            model:SetModelScale(scale, 0)
            state.models[#state.models + 1] = { model = model, place = places[i], lift = -model:OBBMins().z * scale }
        end
    end
    return state
end

-- Is the container too far for what it shows to be drawn (the server's show_distance, 0: never too far)?
function Show.TooFar(ent)
    local limit = ent:GetNW2Int("OGPInv.ShowDistance", 1000)
    if limit <= 0 then return false end
    return EyePos():DistToSqr(ent:GetPos()) > limit * limit
end

-- Draws what the container holds (called by its entity, which has drawn itself).
function Show.Draw(ent, def)
    if Show.TooFar(ent) then return end
    local text = ent:GetNW2String("OGPInv.Shown", "")
    local state = ent.OGPShowState
    if not state or state.key ~= text then
        discard(state)
        state = build(ent, def, text)
        ent.OGPShowState = state
    end
    local up = ent:GetUp()
    for _, shown in ipairs(state.models) do
        local model, place = shown.model, shown.place
        if IsValid(model) then
            model:SetPos(ent:LocalToWorld(Vector(place.x, place.y, place.z)) + up * shown.lift)
            model:SetAngles(ent:LocalToWorldAngles(Angle(place.pitch, place.yaw, place.roll)))
            model:SetupBones()
            model:DrawModel()
        end
    end
end
