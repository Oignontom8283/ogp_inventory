-- What a player may do beyond what everyone does. Everyone picks things up, moves them, uses them and opens the containers that are theirs
-- without any permission; these are the OGP permissions of the rest (given by the ranks of OGP, see OGP Admin; the server console and the
-- host of a game played alone or shared have them all):
--
--   ogp_inventory.containers.manage     make a container permanent, give it to the world, a job or a rank
--   ogp_inventory.containers.open_any   open a container that belongs to another player, job or rank (a locked one stays locked)
--   ogp_core.touch_anything             (OGP Core's) pick up what belongs to another player
--
--   OGP.Inventory.May(ply, OGP.Inventory.MANAGE)  -- true or false; on the client, what the server last said about the local player
--
-- A container that belongs to a rank is opened by the players of that rank and of the ranks that inherit from it. The client is told, for
-- each player, the ranks they are in and what they may do here: the card and the right-click menu show what the server will allow.

local Inventory = OGP.Inventory

Inventory.MANAGE = "ogp_inventory.containers.manage"
Inventory.OPEN_ANY = "ogp_inventory.containers.open_any"
Inventory.TAKE_ANY = "ogp_core.touch_anything"

local SHOWN = { Inventory.MANAGE, Inventory.OPEN_ANY } -- what the client is told
local RANKS_KEY, ALL_RANKS_KEY = "OGPInv.Ranks", "OGPInv.AllRanks"

if SERVER then
    local Permissions = OGP.Permissions
    Permissions.Register(Inventory.MANAGE, { description = "Make containers permanent and give them to the world, a job or a rank", min = "admin" })
    Permissions.Register(Inventory.OPEN_ANY, { description = "Open containers that belong to another player, job or rank", min = "admin" })

    function Inventory.May(ply, id)
        return IsValid(ply) and Permissions.Has(ply, id) == true
    end

    -- The ranks a player is in: their rank and the ones it inherits from ("everyone" last).
    function Inventory.RanksOf(ply)
        local list = {}
        if not (OGP.Ranks and OGP.Ranks.Chain) then return list end
        for _, rank in ipairs(OGP.Ranks.Chain(Permissions.GetRank(ply))) do list[#list + 1] = rank.id end
        return list
    end

    function Inventory.InRank(ply, id)
        for _, rank in ipairs(Inventory.RanksOf(ply)) do
            if rank == id then return true end
        end
        return false
    end

    local function tell(ply)
        if not IsValid(ply) or not ply.SetNW2Bool then return end
        for _, id in ipairs(SHOWN) do ply:SetNW2Bool("OGPInv.May." .. id, Inventory.May(ply, id)) end
        ply:SetNW2String(RANKS_KEY, "," .. table.concat(Inventory.RanksOf(ply), ",") .. ",")
        -- every rank, for the "Owner" menu of the players who may give a container to one
        local all = {}
        if Inventory.May(ply, Inventory.MANAGE) and OGP.Ranks and OGP.Ranks.GetAll then
            for _, rank in ipairs(OGP.Ranks.GetAll()) do all[#all + 1] = rank.id end
        end
        ply:SetNW2String(ALL_RANKS_KEY, table.concat(all, ","))
    end
    Inventory.TellPermissions = tell

    local function tellAll()
        for _, ply in ipairs(player.GetAll()) do tell(ply) end
    end

    hook.Add("PlayerInitialSpawn", "OGPInventory.Permissions", function(ply) timer.Simple(0, function() tell(ply) end) end)
    hook.Add("OGP.RankChanged", "OGPInventory.Permissions", function(player)
        local ply = player and player.GetEntity and player:GetEntity()
        if IsValid(ply) then tell(ply) end
    end)
    hook.Add("OGP.RanksChanged", "OGPInventory.Permissions", tellAll)
    -- a permission given to one player, or an answer of an admin mod (CAMI), has no event: told again now and then
    if timer.Create then timer.Create("OGPInventory.Permissions", 10, 0, tellAll) end
else
    function Inventory.May(ply, id)
        return IsValid(ply) and ply.GetNW2Bool ~= nil and ply:GetNW2Bool("OGPInv.May." .. id, false)
    end

    function Inventory.InRank(ply, id)
        if not IsValid(ply) or not ply.GetNW2String then return false end
        return string.find(ply:GetNW2String(RANKS_KEY, ""), "," .. id .. ",", 1, true) ~= nil
    end

    -- Every rank of the server, as told to a player who may give containers to one.
    function Inventory.AllRanks(ply)
        local list = {}
        if not IsValid(ply) or not ply.GetNW2String then return list end
        for id in string.gmatch(ply:GetNW2String(ALL_RANKS_KEY, ""), "[^,]+") do list[#list + 1] = id end
        return list
    end
end
