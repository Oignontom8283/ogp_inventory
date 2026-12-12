-- The limits of the inventory, and how they are decided.
--
-- Everything can be set for the whole server, in the file garrysmod/data/ogp_inventory/config.txt:
--   slots            how many different stacks an inventory holds
--   max_weight       the total weight it can carry (0: no limit)
--   max_stack        how many of the same thing fit in one slot
--   max_item_weight  the heaviest thing that can go in (the game's weight of the physics object; 0: no limit)
--   limit_<category> how many slots a category can use (0: no limit); every category has its own line
--
-- An addon can set a limit of its own for what it brings (a kind of item, a category, the whole inventory): the lower one counts. A limit
-- that the server wrote in `locked_limits` is not negotiable: whatever the addons ask, the server's value is the one.
--
--   OGP.Inventory.Limits.Set("my_addon", "category.food", 5)         -- at most 5 slots of food, if the server allows more
--   OGP.Inventory.Limits.SetClassStack("my_addon", "my_ammo_box", 3) -- at most 3 boxes in a slot
--   OGP.Inventory.Limits.Effective("slots")                           -- what really applies (math.huge: no limit)

local Inventory = OGP.Inventory
Inventory.Limits = Inventory.Limits or {}
local Limits = Inventory.Limits

local Config = OGP.Config.File("ogp_inventory", {
    description = "Settings of OGP Inventory.\nEdit a value and save the file: the server reads it again by itself.\nA number of 0 means no limit.",
})
Inventory.Config = Config

Config.Add("slots", 30, "How many different stacks an inventory holds",
    { category = "limits", min = 1, max = 1000, integer = true, recommendedMin = 10, recommendedMax = 200 })
Config.Add("max_weight", 0, "The total weight an inventory can carry (the weight of the game's physics objects). 0: no limit",
    { category = "limits", min = 0, max = 1000000 })
Config.Add("max_stack", 64, "How many of the same thing fit in one slot",
    { category = "limits", min = 1, max = 100000, integer = true })
Config.Add("max_item_weight", 100, "The heaviest thing that can go in the inventory (an object that weighs more cannot be picked up). 0: no limit",
    { category = "limits", min = 0, max = 1000000 })
Config.Add("locked_limits", "", "Limits that addons cannot lower, separated by commas: slots, weight, stack, item_weight, category.<name>",
    { category = "limits", maxLength = 200 })

Config.Add("max_item_size", 32, "The biggest thing that can go in the inventory: the longest side of its box, in units (a small crate is about 40). Weapons are not measured. 0: no limit",
    { category = "limits" })
Config.Add("pickup_distance", 150, "How far from an object a player can be to pick it up",
    { category = "pickup", min = 10, max = 2000 })
Config.Add("require_owner", true, "A player can only pick up what they own, when the server knows who owns it (CPPI: FPP, DarkRP...)",
    { category = "pickup" })
Config.Add("allow_constrained", false, "Objects that are welded, roped or otherwise linked to another can be picked up",
    { category = "pickup" })

Config.Add("keep_inventory", "never", "What becomes of an inventory when its player leaves or the server stops: never (it is lost), session (kept until the server stops: the player finds it when they come back), database (kept in the OGP database, across restarts)",
    { category = "keeping", enum = { "never", "session", "database" } })
Config.Add("inventory_per_job", false, "Each job has an inventory of its own: changing job puts the inventory away and takes out the one of the new job (kept as keep_inventory says)",
    { category = "keeping" })
Config.Add("clear_on_job_change", false, "The inventory is emptied when the player changes job (when inventory_per_job is off)",
    { category = "keeping" })

Config.Add("permanent_moves", false, "A permanent container: false = it always comes back to the place it was made permanent at; true = it comes back where it was last frozen with the physgun",
    { category = "containers" })

Config.Add("container_distance", 150, "How far from a chest a player can be to open it (and to keep it open)",
    { category = "containers", min = 10, max = 2000 })
Config.Add("show_distance", 1000, "How far the things a container shows of what it holds (the plastic crate, the display table) are drawn, in units (1000 is about 19 m). 0: always",
    { category = "containers", min = 0, max = 20000 })
Config.Add("container_cells", 20, "How many cells the chest that comes with the addon (ogp_chest) has",
    { category = "containers", min = 1, max = 500, integer = true })

Config.Add("weapon_weight", 3, "Weight of a weapon in the inventory (weapons have no mass in the game)",
    { category = "weights", min = 0, max = 1000 })
Config.Add("ammo_weight", 0.01, "Weight of one unit of ammunition in the inventory",
    { category = "weights", min = 0, max = 100 })

-- What the server says --------------------------------------------------------------------------------------------------------------------

-- The line of the file that holds the server's value of a limit.
local FILE_KEYS = { slots = "slots", weight = "max_weight", stack = "max_stack", item_weight = "max_item_weight" }

local function fileKey(key)
    if FILE_KEYS[key] then return FILE_KEYS[key] end
    local category = string.match(key, "^category%.(.+)$")
    return category and ("limit_" .. category) or nil
end

local function isLimit(key) return fileKey(key) ~= nil end

-- The server's value of a limit; math.huge when it has none (0 in the file).
function Limits.Global(key)
    local line = fileKey(key)
    local value = line and Config[line]
    if type(value) ~= "number" or value <= 0 then return math.huge end
    return value
end

function Limits.IsLocked(key)
    for word in string.gmatch(string.lower(Config.locked_limits or ""), "[^,%s]+") do
        if word == key then return true end
    end
    return false
end

-- What addons ask --------------------------------------------------------------------------------------------------------------------------

local asked = {}      -- key -> { addon -> value }
local classStack = {} -- class -> { addon -> value }

local function checkValue(value, where)
    if type(value) ~= "number" or value ~= value or value <= 0 then
        error("OGP.Inventory.Limits." .. where .. ": the limit must be a number above 0", 3)
    end
end

-- An addon limits something it brings. Returns false (and nothing changes) if the key is not a limit of the inventory.
function Limits.Set(addon, key, value)
    if type(addon) ~= "string" or addon == "" then error("OGP.Inventory.Limits.Set: say which addon asks", 2) end
    if not isLimit(key) then error("OGP.Inventory.Limits.Set: '" .. tostring(key) .. "' is not a limit (slots, weight, stack, item_weight, category.<name>)", 2) end
    checkValue(value, "Set")
    asked[key] = asked[key] or {}
    asked[key][addon] = value
end

function Limits.Clear(addon, key)
    if asked[key] then asked[key][addon] = nil end
end

-- How many of a class fit in one slot.
function Limits.SetClassStack(addon, class, value)
    if type(addon) ~= "string" or type(class) ~= "string" then error("OGP.Inventory.Limits.SetClassStack: give an addon and a class", 2) end
    checkValue(value, "SetClassStack")
    classStack[class] = classStack[class] or {}
    classStack[class][addon] = value
end

-- What applies ------------------------------------------------------------------------------------------------------------------------------

local function lowest(start, values)
    local result = start
    for _, v in pairs(values or {}) do
        if v < result then result = v end
    end
    return result
end

-- The limit that applies: the server's, lowered by the addons' unless the server locked it. math.huge: no limit.
function Limits.Effective(key)
    local global = Limits.Global(key)
    if Limits.IsLocked(key) then return global end
    return lowest(global, asked[key])
end

-- How many of an item fit in one slot: the limit of the server, lowered by what the handler of the item says and by what addons set for
-- its class (all of it unless the server locked the stack).
function Limits.StackFor(handler, class)
    local stack = Limits.Effective("stack")
    if Limits.IsLocked("stack") then return stack end
    if handler and type(handler.maxStack) == "number" and handler.maxStack > 0 and handler.maxStack < stack then stack = handler.maxStack end
    return lowest(stack, classStack[class])
end

-- Every limit as a table, for the display (0 means no limit there).
function Limits.Snapshot(categories)
    local function number(v) return v == math.huge and 0 or v end
    local snapshot = {
        slots = number(Limits.Effective("slots")), weight = number(Limits.Effective("weight")),
        stack = number(Limits.Effective("stack")), item_weight = number(Limits.Effective("item_weight")), categories = {},
    }
    for _, id in ipairs(categories or {}) do snapshot.categories[id] = number(Limits.Effective("category." .. id)) end
    return snapshot
end
